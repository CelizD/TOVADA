# Candidato de cierre técnico — fase 01

Fecha: 2026-12-06. Rama: feature/fase-1.

## Evidencia verificada

- CI #34: https://github.com/CelizD/TOVADA/actions/runs/47710803051
- Commit: 8fa36692f6cba65d6faca8ccd40363a857352674
- Artefacto: https://github.com/CelizD/TOVADA/actions/runs/47710803051/artifacts/16013092839
- SHA256 ZIP: 4f29703b8142aa76755d8ef197f5943fe6e03e0094c8bb2384a11aa9e9be0fa3
- ZIP descargado y sus 18 entradas de SHA256SUMS.txt recalculadas: todas coinciden.
- ID de imagen local (no digest de manifiesto OCI): sha256:d6eeaa5f919a457e9dcf1d8201dc0b3198201dd3fda6b8406b3efd5b7b358e0d
- SHA256 lockfile: c2995a95ef049920b5acb07a2fd0d8410043ce1a94f4f37bfdce36db8cda20f1

CI confirmó instalación congelada, auditorías npm, pruebas de dominio, TypeScript, ESLint, formato, unitarias, build, E2E y accesibilidad standalone y Docker, controles de runtime, licencia Inter, escáneres cero resultados, SBOM e integridad de manifiesto fuente. Evidencia de CI anterior no sustituye CI del candidato final.

## Decisiones de dependencias

Sharp 0.35.6 (Apache-2.0) resuelve desde Next.js y produjo WebP de 64 x 64, 66 bytes. Conservar. TypeScript 5.8.3 (Apache-2.0) figura físicamente en standalone. Mantener por ahora: no se ha demostrado que podar archivos trazados por Next.js sea seguro. No se declara reducción adicional del runtime. cn directo eliminado, shadcn movido a desarrollo.

## Licencias

El inventario del runtime confirma cinco paquetes compilados de Next.js sin versión, licencia ni avisos locales: babel-packages, busboy, constants-browserify, ignore-loader, querystring-es3. Otros tres registros NOASSERTION corresponden a identificadores propios. No atribuir licencia o versión por semejanza de nombre. Preservar avisos de origen y completar revisión de redistribución antes de entregar imágenes a terceros. Inter OFL ya comprobada byte a byte. GPL/LGPL y demás obligaciones del sistema y bibliotecas nativas requieren revisión aplicable a distribución. No se acredita cumplimiento legal integral.

## Riesgos y límites

- Cero CVE detectadas en CI #34 no garantiza ausencia de vulnerabilidades futuras o no cubiertas.
- Procedencia firmada no implementada: GitHub Artifact Attestations para repositorios privados requiere Enterprise Cloud (https://docs.github.com/en/actions/how-tos/secure-your-work/use-artifact-attestations/use-artifact-attestations). No se ha confirmado la suscripción de esta cuenta. No hacer público el repositorio ni habilitar servicios externos sin permiso. Identidad commit/imagen/lockfile y hashes no equivalen a firma SLSA.
- La revisión manual de accesibilidad fue comunicada como correcta por el propietario (14/14), sin metadatos completos; no es certificación WCAG.
- Los artefactos de CI tienen retención de 90 días; conservar copia para auditoría duradera.
- No se ha probado un fallo real de cada escáner en el nuevo flujo independiente; ambos aprobaron.
- No se ha realizado pentest exhaustivo ni validación de protección efectiva de main mediante PR.
- La aprobación de riesgos corresponde al propietario, no a este informe.

## Cierre

Actualizar manifiesto versionado, validar CI final, resolver o aceptar explícitamente pendientes de alcance, firmar acta y autorizar PR/merge por separado. Fase 02 no iniciada.
