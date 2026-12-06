> Informe histórico de la auditoría anterior. Para estado vigente consultar phase-01-final-review.md y phase-01-risk-register.md.

# Informe de pruebas — fase 01

## Ejecutado en esta auditoría
- ZIP: íntegro; 110 archivos.
- Node 22.16.0 y tsc global 5.8.3: compilación temporal de domain, contracts y ui con los argumentos del script original; Node test: 10/10. No se ejecutó literalmente pnpm exec por ausencia de pnpm.
- tsc -p para seis paquetes y worker: 7/7.
- SHA256: 21 discrepancias y una ruta ausente en manifiesto principal; tres discrepancias en documental. Ver archivos adjuntos.

## Evidencia anterior comunicada por usuario
- TS 8/8, Vitest 7/7, Playwright 17/17 (incluye 11 accesibilidad), ESLint estricto, build, auditorías npm sin hallazgos; CI verde confirmado por usuario.
- Reporte Docker incluido: 0 críticos, 0 altos, 1 medio, 27 bajos. Histórico, no escaneo nuevo.

## No ejecutado aquí
Instalación frozen, pnpm audit, web typecheck, ESLint, Vitest, Next build, Playwright, Docker y Scout: pnpm y Docker no disponibles; dependencias no instaladas. No se certifica WCAG ni seguridad total.
