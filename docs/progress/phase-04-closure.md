# Fase 04 — Acta de cierre técnico

- Fecha de evidencia UTC: 2026-12-07.
- Rama: `feature/fase-4`. Base de fase: `f6611d02d017c822822180e7ed5dfb3193bfcfc2`.
- Commit funcional verificado: `6942b600c1feff3ba62bd55a49f0bb72709f578c`.
- Alcance técnico verificado: RD-04.01–04, FR-32, cobertura incremental de FR-39 y FR-40, AT-32 y los controles de inmutabilidad y redacción de AT-40 aplicables a la configuración de sucursal.

| Entrega | Evidencia |
| --- | --- |
| RD-04.01 · Alta transaccional de empresa y primera sucursal | [CI #60](https://github.com/CelizD/TOVADA/actions/runs/47745963781) |
| RD-04.02 · Moneda de operación, zona IANA, corte y día operativo | [CI #61](https://github.com/CelizD/TOVADA/actions/runs/47751532935) |
| RD-04.03 · Selector de empresa y sucursal | [CI #64](https://github.com/CelizD/TOVADA/actions/runs/47756164449) |
| RD-04.04 · Auditoría de cambios de configuración | [CI #65](https://github.com/CelizD/TOVADA/actions/runs/47757764251) |

## Criterio de salida

En Supabase desechable, el alta creó empresa, sucursal y propietario en una transacción, con reintentos idempotentes y rollback ante un fallo tardío. La Data API limitó la visibilidad a las empresas y sucursales autorizadas, incluyendo la denegación de una sucursal sin asignación dentro de la misma empresa. El selector revalidó el acceso y aisló las selecciones entre sesiones.

La edición de configuración aplicó control de versión y calculó el día operativo con el corte local, incluidos cambios de horario. Cada cambio efectivo de valores generó un evento privado con los valores antes y después. Las pruebas comprobaron permisos de solo anexado, redacción, rechazo de ediciones obsoletas y reversión de la configuración si falla el registro.

Las cuatro migraciones de fase se versionaron en `supabase/migrations/`. [CI #65](https://github.com/CelizD/TOVADA/actions/runs/47757764251) reprodujo el historial desde cero y aprobó las regresiones de Auth y Data API, pruebas SQL, lint, TypeScript, build, navegador, accesibilidad y validación del contenedor. El resumen `configuration-audit.json` está en el [artefacto de seguridad](https://github.com/CelizD/TOVADA/actions/runs/47757764251/artifacts/16033472095).

## Integración

El cambio documental incorpora este acta, el estado, el README y la verificación del manifiesto SHA256 versionado en CI. El PR hacia `main` es el registro de integración. Su aprobación técnica exige CI verde sobre el PR y, tras el merge autorizado, se verifica el commit resultante en `main`.

La evidencia corresponde al runner desechable y a bases de prueba. El catálogo pertenece a Fase 05. La retención y la exportación independiente de auditoría siguen como controles operativos pendientes.
