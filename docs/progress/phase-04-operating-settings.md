# Fase 04 · RD-04.02

- Rama: `feature/fase-4`. Base: `78d5416cb84c6e33aef4be230417f1de0a0678b6` ([CI #60](https://github.com/CelizD/TOVADA/actions/runs/47745963781)).
- Estado: implementación en revisión de CI. Alcance parcial de FR-32 y FR-39, con DB-02, BRD-004 y BRD-109.
- Los criterios de salida de fase y la cobertura completa de AT-39 siguen en el roadmap.

En **Mi cuenta → Configuración de sucursales** se pueden consultar la moneda de operación, la zona IANA, la hora local de corte y el día operativo actual. La edición acepta MXN y USD, igual que el alta inicial. La moneda base contable de la empresa conserva su valor. Los cambios de sucursal configuran operaciones posteriores. Los módulos que confirmen operaciones deberán fijar su propia fecha comercial, según DB-02 y BRD-004.

El límite del día operativo se compara como instante UTC, a partir de la fecha local, la zona IANA y la hora configurada. En los cambios de horario se aplica la resolución de PostgreSQL: para un corte repetido se usa la segunda ocurrencia y para una hora inexistente se conserva el desplazamiento respecto al salto. Así el día operativo cambia una vez por corte.

La vista `api.my_branch_operating_settings` aplica `branches.read` al tenant y a la sucursal. El RPC `api.update_branch_operating_settings` exige también `branches.write`, sesión vigente y segundo factor si la cuenta lo tiene habilitado. El RPC comprueba la versión vigente y devuelve conflicto ante cambios concurrentes. El único rol con permisos de actualización sobre esas columnas es de uso interno. El comando persiste el usuario responsable en la membresía `updated_by` y aumenta la versión de la fila.

La migración es aditiva y usa las columnas existentes. Las pruebas de CI cubren el corte y el horario de verano en Tijuana, las concesiones de escritura, el guardado por navegador, la persistencia, la versión anterior y el acceso cruzado en Supabase desechable. El selector de contexto corresponde a RD-04.03 y el historial de cambios de configuración a RD-04.04.
