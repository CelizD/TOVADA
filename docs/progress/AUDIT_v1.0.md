# TAVORA — Fase 00: auditoría y decisiones técnicas
Versión 1.0 | Estado: revisión documental parcial, pendiente de aprobación humana

## 1. Alcance y método
Se inspeccionó el inventario local de los 13 Markdown y el ZIP, se contrastaron secciones de autoridad, dependencias, decisiones abiertas, contratos de sincronización, seguridad, finanzas y puertas de aceptación. No se dispone de repositorio de código, infraestructura ni pruebas ejecutables. Esta revisión dirigida no equivale a lectura exhaustiva de cada contrato ni certificación. Los números de línea corresponden a los originales v1.0. No se modifican originales.

## 2. Hallazgos y acciones
| ID | Prioridad | Evidencia | Acción y criterio de cierre | Puerta |
|---|---|---|---|---|
| H01 | Media | Roadmap líneas 6,55: diez documentos; AGENTS §2 enumera trece | Actualizar inventario a 13, verificar rutas y hashes | 00 |
| H02 | Alta | API §8 línea 538 incluye actor/cliente en clave; SECX-054 línea 121 no lo especifica; DA línea 196 usa scope | Definir scope canónico por tenant, comando y sujeto estable cuando proceda; referencias PSP y operación financiera únicas independientemente de actor. Probar reintento con actor distinto, hash distinto y expiración | 02/06/07 |
| H03 | Alta | Roadmap línea 17 anticipa stock en 06, finanzas en 07 y consumo en 09; línea 359 completa dominios en 10–13 | Formalizar cortes verticales: reserva, consumo, costo y asiento mínimos antes de primer comando que los necesita; no duplicar libros. Añadir dependencias y pruebas | 01 diseño; 06 ejecución |
| H04 | Alta | API §12 ejemplo parcial y §14 pendientes | OpenAPI completo por corte, schemas request/response, errores, seguridad, permisos, estados y pruebas contractuales antes de publicar ruta | 01 base; cada módulo |
| H05 | Alta | DA §12 reconoce diccionario incompleto | DDL versionado, defaults, tipos, FK compuestas, índices, RLS y pruebas de aislamiento; inventario de extensiones físicas | 02 |
| H06 | Alta | Offline §06 línea 107 requiere sequence/grantId/snapshotId; API §10 no los enumera | Contrato único de concesión, batch, snapshot, cursor, evidencia y resolución; prueba de replay y pérdida de ACK | 21; diseño 01 |
| H07 | Alta | Offline OF-009 y §15: cuotas y antigüedad sin aprobar | Offline de escritura deshabilitado por defecto; definir cuotas, expiración, custodia y recuperación antes de piloto offline | 21/24 |
| H08 | Alta | Financial Engine §14: plan de cuentas, FX, redondeo fiscal y mermas pendientes | Revisión contable/fiscal, vectores aprobados y precisión física alineada; sin impuestos inventados | 06/07/13/18 según efecto |
| H09 | Alta | API §14 y DA §12: permisos exactos pendientes | Catálogo único permiso→rol→acción→alcance→prueba negativa, sin confiar en metadata editable | 03 |
| H10 | Alta | Roadmap §02 línea 14: MVP requiere offline, reportes y seguridad aunque estén en fases posteriores | Definir release MVP como subconjunto certificado, no como final automático de fase 13; adelantar capacidades mediante ADR y puertas equivalentes | 00/24 |
| H11 | Alta | MS §24 y Deployment §16: proveedor, backups y capacidad sin verificar | Aprobar topología, presupuesto y región; probar restauración y carga; no prometer SLA | 02/25 |
| H12 | Alta | Testing §16: sin migraciones, sandbox, dispositivos ni CI | Crear infraestructura de prueba por fase, evidencias por commit; ninguna prueba se declara aprobada | 01–25 |
| H13 | Media | UI §16: logo, contraste, rutas y atajos pendientes | Aprobar tokens provisionales, comprobar WCAG, pruebas de cajeros y hardware | 01/05/21 |
| H14 | Alta | Security §16: MFA, retención, soporte, PCI y privacidad pendientes | Aprobar controles de identidad y soporte antes de acceso real; revisión legal y contractual antes de producción | 03/25 |
| H15 | Alta | MS §24: marca, planes, PSP y PAC sin validación | Validar marca, precios, proveedores y obligaciones; no habilitar cobros o CFDI sin certificación | 18/20/24 |

H01 es inconsistencia textual confirmada. H02 y H06 son diferencias de detalle contractual confirmadas, no bugs ejecutados. H03/H10 son riesgos de secuenciación ya parcialmente reconocidos en el roadmap; los demás son brechas declaradas por las fuentes. Prioridad alta significa bloqueo de la capacidad afectada, no necesariamente de toda la fase 01.

## 3. Registro de decisiones propuestas (ninguna aprobada)
| ADR | Propuesta | Alternativa / motivo | Responsable de aprobación | Límite |
|---|---|---|---|---|
| 001 | Monolito modular Next.js/React/TS estricto, pnpm workspace | Microservicios: mayor complejidad inicial | Propietario + técnico | 01 |
| 002 | PostgreSQL/Supabase, ambientes aislados; versiones exactas tras verificar documentación | Self-hosted si residencia/costo exige | Técnico + propietario | 02 |
| 003 | Piloto administrado, worker durable independiente; Docker portable | VPS híbrido si presupuesto/control prima | Propietario + operaciones | 02/24 |
| 004 | MXN base por defecto, USD autorizado, es-MX/en-US, zona IANA por sucursal | Moneda única simplifica pero limita mercado | Producto + contador | 06 |
| 005 | Decimal exacto, importes API string, cantidad 6, costo 8, importe interno 6, FX 10 decimales propuestos | No usar float; verificar máximos y redondeo fiscal | Técnico + contador | 06 |
| 006 | Promedio ponderado para valoración, FEFO físico, snapshots inmutables | FIFO contable si revisión lo exige | Contador + producto | 06/10 |
| 007 | Reserva al confirmar, consumo al preparar/cumplir, ingreso al cumplimiento, reversión explícita | No confundir captura con ingreso | Contador + producto | 06 |
| 008 | REST /api/v1, OpenAPI 3.1, outbox durable, idempotencia transaccional | Realtime no sustituye persistencia | Técnico | 01 |
| 009 | RLS y FK compuestas, autorización central, MFA propietarios propuesto, mínimo privilegio | No confiar solo en UI o JWT obsoleto | Seguridad | 02/03 |
| 010 | Offline efectivo provisional, máximo 8h propuesto, apagado hasta cuotas y pruebas | Solo lectura si riesgo no aceptable | Producto + seguridad | 21 |
| 011 | PSP/PAC agnósticos, sandbox, no almacenar PAN/CVV, no asumir tasa fronteriza | Selección tras contratos y normativa | Propietario + fiscal | 07/18 |
| 012 | Piloto cafetería de mostrador, restaurante después; MVP con reportes, offline y seguridad certificados | Panadería requiere producción | Producto | 00 |
| 013 | Vitest, Playwright, pgTAP, fast-check; cobertura ramas 80% general/90% crítica propuesta | Ajuste justificado sin reducir invariantes | Técnico + QA | 01 |
| 014 | SLO 99.9%, RPO 15 min, RTO 4h como objetivos | Ajustar a presupuesto y evidencia | Operaciones | 24 |
| 015 | Paleta original, Inter, WCAG 2.2 AA objetivo | Revisar contraste y usabilidad | Producto + diseño | 01 |
| 016 | Retención por clase, backups cifrados, restauración ensayada | No fijar retención legal sin revisión | Legal + operaciones | 02/25 |
| 017 | Precios 349/699/1299 MXN preliminares, sin activación automática | Validar costos y mercado | Propietario | 20 |

## 4. Plan de fase 01 (no ejecutado)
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

## 7. Inventario verificado (SHA-256)

Los 13 archivos del ZIP coinciden byte a byte con los originales locales.

| Archivo | SHA-256 |
|---|---|
| docs/specifications/TAVORA_API_SPECIFICATION_v1.0.md | `9b06ec2ff2a106af2deef24db668dfd741301ac437968ac554b3260fd40e0b0e` |
| docs/specifications/TAVORA_BUSINESS_RULES_v1.0.md | `7616cf2077f5b6ec221225a35354df6192217652aabeac4993b062dc31a2818d` |
| docs/specifications/TAVORA_DATABASE_ARCHITECTURE_v1.0.md | `7036419ab99e851382d7a8bf2319bfcbac22c434b05068ab1524660e33d5ef66` |
| docs/specifications/TAVORA_DEPLOYMENT_GUIDE_v1.0.md | `081b20b2e81491283e25aeca3d524201aa932d3f94ba3fb5ef31a684d4e1ed82` |
| docs/specifications/TAVORA_DEVELOPMENT_ROADMAP_v1.0.md | `8bd69e2072d41d42ae9ca4cdb645872fa697a2737a06c750f951ed704e76e32b` |
| docs/specifications/TAVORA_FINANCIAL_ENGINE_v1.0.md | `739cefb2adb70e3ac38aefd63dede21a16b496ad2ff00a04aa5d18dce43710d6` |
| docs/specifications/TAVORA_MASTER_PROMPT_v1.0.md | `0b22d832a1e3a0fdb6335c42252d6db35a3e940aac1a780f8f74832307b2fac5` |
| docs/specifications/TAVORA_Master_Specification_v1.0.md | `5290a20aaae28da6ee0418e178d9144ca5cd04eda25db3572e9416cd419ac5a6` |
| docs/specifications/TAVORA_OFFLINE_ARCHITECTURE_v1.0.md | `9a3a131d52196e7ea2f2ad29a760c9bbfa716ca1c7023b7f7723d8f0ce7d4172` |
| docs/specifications/TAVORA_SECURITY_SPECIFICATION_v1.0.md | `83d7e3383784c78384392f1504208ed7fc5f4df9ed699039cb35fd1430052651` |
| docs/specifications/TAVORA_TESTING_SPECIFICATION_v1.0.md | `ef2222311321dda9c83fc18f2112b407d2fb298efdd5743bca2dfa83b5272abc` |
| docs/specifications/TAVORA_UI_UX_DESIGN_SYSTEM_v1.0.md | `a78056745a2a53780e7222af4d6c05624a882272baec79155142789895062bf3` |
| AGENTS.md | `cc531686511426e6eef6dbf12f475baa2d84c13c7b8f56176066227ca1873989` |
