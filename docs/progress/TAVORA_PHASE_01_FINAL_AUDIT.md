> Informe histórico de la auditoría anterior. Para estado vigente consultar phase-01-final-review.md y phase-01-risk-register.md.

# TAVORA — Auditoría de cierre, fase 01

Estado: candidato, no cerrado. Fuente: TAVORA_FASE_01_AUDITORIA.zip, 110 archivos, ZIP íntegro. Revisión estática dirigida, no auditoría exhaustiva de todos los componentes ni pentest.

| Requisito | Evidencia | Estado |
|---|---|---|
| RD-01.01 | Monorepo, pnpm-lock.yaml | Presente |
| RD-01.02 | TS estricto, ESLint, build CI | CI verde comunicado por usuario |
| RD-01.03 | Contratos, dinero, eventos | Presente; endurecimiento pendiente |
| RD-01.04 | CI Ubuntu 24.04, tokens, smoke | Presente; accesibilidad manual pendiente |

## Hallazgos
- AUD-01 Alta de integridad documental: SHA256SUMS.txt: 21 discrepancias y una ruta ausente. No demuestra manipulación. Regenerar tras cambios aprobados.
- AUD-02 Media: manifiesto documental: tres discrepancias. Conservar inventario histórico o regenerar con alcance explícito.
- AUD-03 Media: docs/progress/phase-01-final-review.md y STATUS.md no reflejan CI ni avances recientes. Actualizar sin borrar evidencia histórica.
- AUD-04 Media: packages/domain/src/index.ts: addMoney comprueba suma y coincidencia de moneda, no valida cada operando construido externamente. Validar moneda, bigint y rango en límites públicos; probar cancelación de operandos fuera de rango y monedas inválidas.
- AUD-05 Media: apps/web/package.json usa next start con standalone. Unificar con scripts/start-standalone.mjs o eliminar script ambiguo. Root start ya correcto para uso local.
- AUD-06 Media: packages/ui/src/index.ts y globals.css duplican tokens; distinguir acento de marca y acento semántico, definir fuente de verdad.
- AUD-07 Media preventiva: Button sin type explícito por defecto puede enviar formularios. Los dos usos actuales sí declaran type. Preservar asChild al corregir.
- AUD-08 Media: Dockerfile fija digests pero apt upgrade usa repositorios cambiantes. Registrar digest final y SBOM; no eliminar actualizaciones de seguridad para conseguir reproducibilidad.
- AUD-09 Media: tests/unit/foundation-web.test.ts prueba un código HTTP; ampliar tabla completa, requestId y errores negativos. No hay endpoints comerciales todavía.
- AUD-10 Media: layout.tsx usa next/font/google; compilación depende de red externa. Considerar fuente local con licencia y verificación.
- AUD-11 Baja: format:check no se ejecuta en CI. Acordar política y normalizar antes de hacerlo obligatorio.
- AUD-12 Media: revisión manual WCAG y escaneo de imagen del commit final no acreditados.

No se detectaron coincidencias de patrones comunes de secretos en la búsqueda preliminar; no equivale a un escaneo completo ni de historial Git. No se comprobó el repositorio remoto ni aplicación efectiva de ruleset. No se modificó el código. Fase 02 no autorizada.
