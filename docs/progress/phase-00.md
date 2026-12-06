# Fase 00 — revisión v1.1
Estado: ABIERTA. H01 corregido; H02/H03/H06/H10 armonizados a nivel de diseño, pendientes de aprobación y pruebas. H04/H05/H07–H09/H11–H15 permanecen abiertos según sus puertas.


Entrada: aprobación de ADR 001, 008, 013, 015 y alcance piloto; confirmar repositorio, permisos y herramientas. ADR 002 debe decidirse antes de integrar proveedor; si se difiere, solo contratos portables. No instalar versiones arbitrarias: consultar documentación oficial y compatibilidad, registrar versiones exactas y lockfile.

| Tarea | Entregable | Prueba de salida |
|---|---|---|
| RD-01.01 | package.json, pnpm-workspace.yaml, lockfile, apps/web, apps/worker, packages/domain, contracts, database, ui, integrations, offline | Instalación limpia reproducible, límites de importación, sin secretos |
| RD-01.02 | tsconfig estricto, lint, scripts build/typecheck, README y .env.example sin credenciales | lint/typecheck/build exitosos en checkout limpio |
| RD-01.03 | Contratos base de error, dinero, eventos, identidad contextual; OpenAPI base | Validación de esquemas, decimal sin float, errores sin datos sensibles, fixtures válidos e inválidos |
| RD-01.04 | CI, tokens visuales, smoke, STATUS y ADR | Pipeline verde, artefactos de evidencia, smoke accesible, sin despliegue automático a producción |

Orden: inspeccionar → plan → aprobación → implementar → probar → revisar diff → registrar evidencia → solicitar aprobación. No crear módulos de venta, tablas productivas ni integraciones reales en fase 01. No hacer commits o despliegues sin autorización aplicable.

## 5. Matriz de trazabilidad inicial
MS FR01–42 define alcance; BRD define invariantes; DA define persistencia; SECX define controles; FE define efectos monetarios; API define transporte; UX define presentación; OF define comportamiento local; Testing define pruebas; Roadmap define RD; Deployment define releases; MP y AGENTS gobiernan ejecución. Por cada FR registrar requisito, regla, endpoint, permiso, tabla, prueba, fase, commit, evidencia y aprobador. La matriz exhaustiva de los 42 FR por endpoint/tabla/prueba queda pendiente: no sustituirla por correspondencias inventadas.

## 6. Puerta de salida de fase 00
- [x] Inventario de 13 archivos y comprobación de ZIP.
- [x] Registro inicial de hallazgos y decisiones propuestas.
- [x] Plan de fase 01 redactado.
- [ ] Auditoría exhaustiva de estados, campos, permisos y trazabilidad FR.
- [ ] Resolución aprobada de contradicciones que afectan fase 01.
- [ ] Aprobación humana de alcance y ADR necesarios.
- [ ] Identificación de responsables, piloto, presupuesto y repositorio.
- [ ] Validación vigente de documentación de proveedores cuando corresponda.

Resultado: NO-GO para declarar fase 00 cerrada; GO condicionado para preparar fase 01 tras aprobación. No se ejecutó código, pruebas de producto, cambios de infraestructura ni despliegues. Los originales se conservan. Las decisiones diferibles bloquean únicamente la fase/capacidad afectada.


No se autoriza fase 01 automáticamente.
