# Pruebas del candidato

| Control | Resultado | Fuente |
|---|---|---|
| Node local | 13/13 | Reejecución independiente Node 22.16.0 / TS global 5.8.3 |
| TS sin dependencias externas | 7/7 | Reejecución independiente |
| Frozen install, auditorías pnpm | Correcto, 0 conocidas | Consola del propietario |
| TS workspace, ESLint, Prettier | 8/8, sin errores | Consola del propietario |
| Vitest | 24/24 | Consola del propietario |
| Build Next | Correcto | Consola del propietario |
| Playwright | 17/17 | Consola del propietario |
| Repetición contraste tablet | 10/10 | Consola del propietario, revisión previa |
| CI PR final | Pendiente | Sin evidencia |

Un fallo de contraste tablet anterior no se reprodujo; causa no determinada. Las repeticiones no son casos distintos. pnpm y Docker no disponibles en entorno de revisión independiente; no se repitieron build, navegador ni auditorías. TAP independiente: evidence/phase-01-independent-node.txt.
